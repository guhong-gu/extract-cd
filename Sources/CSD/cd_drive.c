/*
 * cd_drive.c — macOS 光盘直读层（IOKit + raw disk ioctl）
 *
 * 方案说明：
 *   macOS 的 `IOCDMediaBSDClient` 提供了一组针对 CD 介质的 ioctl：
 *     - DKIOCCDREAD     按 2352 字节读取 CD-DA 音频扇区
 *     - DKIOCCDSETSPEED 设置光驱读取速度（真正的转速控制）
 *     - DKIOCCDGETSPEED 读取当前速度
 *   真正的设备节点是 /dev/rdiskN（音频 CD 也会生成），可以以只读方式打开，
 *   无需卸载系统挂载的 cddafs 卷，也无需 SCSITask 独占访问。
 *
 *   TOC 则来自 IOCDMedia 的 "TOC" 属性（CDTOC 结构），同样不需要独占设备。
 *
 *   这一层只负责和硬件对话，重试与写文件策略都在 Swift 层。
 */
#include "cd_drive.h"

#include <IOKit/IOKitLib.h>
#include <IOKit/IOBSD.h>
#include <IOKit/storage/IOCDMediaBSDClient.h>
#include <IOKit/storage/IOCDTypes.h>
#include <IOKit/storage/IOCDMedia.h>

#include <CoreFoundation/CoreFoundation.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define MAX_DRIVES 8

typedef struct {
    io_service_t  service;      /* 保留光驱服务，用于查 TOC */
    uint64_t      unit_id;
    cd_drive_info info;
} drive_entry;

static drive_entry  g_drives[MAX_DRIVES];
static int          g_drive_count = 0;
static int          g_scanned     = 0;
static int          g_fd          = -1;
static char         g_bsd[32];
static char         g_last_error[512];

static void set_error(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(g_last_error, sizeof(g_last_error), fmt, ap);
    va_end(ap);
}

const char *cd_last_error(void)
{
    return g_last_error[0] ? g_last_error : "未知错误";
}

/* ------------------------------------------------------------------ */
/* 光驱枚举                                                           */
/* ------------------------------------------------------------------ */

static CFTypeRef find_prop_up(io_registry_entry_t entry, CFStringRef key)
{
    io_registry_entry_t cur = entry;
    CFTypeRef value = NULL;

    IOObjectRetain(cur);
    for (int depth = 0; depth < 10; depth++) {
        value = IORegistryEntryCreateCFProperty(cur, key, kCFAllocatorDefault, 0);
        if (value) {
            IOObjectRelease(cur);
            return value;
        }
        io_registry_entry_t parent = 0;
        if (IORegistryEntryGetParentEntry(cur, kIOServicePlane, &parent) != KERN_SUCCESS) {
            break;
        }
        IOObjectRelease(cur);
        cur = parent;
    }
    IOObjectRelease(cur);
    return NULL;
}

static void copy_cf_string(CFTypeRef value, char *out, size_t out_size)
{
    out[0] = '\0';
    if (!value) return;
    if (CFGetTypeID(value) == CFStringGetTypeID()) {
        CFStringGetCString((CFStringRef)value, out, (CFIndex)out_size, kCFStringEncodingUTF8);
    }
    CFRelease(value);
}

static uint64_t parent_registry_id(io_service_t service)
{
    io_registry_entry_t parent = 0;
    uint64_t ident = 0;
    if (IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS) {
        IORegistryEntryGetRegistryEntryID(parent, &ident);
        IOObjectRelease(parent);
    }
    return ident;
}

/* 在子对象中查找第一个 IOMedia，并取其 BSD 名 */
static int find_media_child(io_service_t service, char *bsd_out, size_t bsd_size)
{
    bsd_out[0] = '\0';

    io_iterator_t it = 0;
    if (IORegistryEntryGetChildIterator(service, kIOServicePlane, &it) != KERN_SUCCESS) {
        return 0;
    }

    int found = 0;
    io_object_t child;
    while ((child = IOIteratorNext(it))) {
        io_name_t cls;
        IOObjectGetClass(child, cls);
        if (strncmp(cls, "IOMedia", 7) == 0) {
            found = 1;
            copy_cf_string(IORegistryEntryCreateCFProperty(child, CFSTR(kIOBSDNameKey),
                                                           kCFAllocatorDefault, 0),
                           bsd_out, bsd_size);
            if (bsd_out[0] != '\0') {
                IOObjectRelease(child);
                break;
            }
        }
        IOObjectRelease(child);
    }
    IOObjectRelease(it);
    return found;
}

static void read_drive_properties(io_service_t service, cd_drive_info *info)
{
    memset(info, 0, sizeof(*info));

    copy_cf_string(find_prop_up(service, CFSTR("Vendor Name")), info->vendor, sizeof(info->vendor));
    copy_cf_string(find_prop_up(service, CFSTR("Product Name")), info->product, sizeof(info->product));
    copy_cf_string(find_prop_up(service, CFSTR("Product Revision Level")),
                   info->revision, sizeof(info->revision));
    copy_cf_string(find_prop_up(service, CFSTR("USB Serial Number")),
                   info->serial, sizeof(info->serial));
    if (info->serial[0] == '\0') {
        copy_cf_string(find_prop_up(service, CFSTR("Serial Number")),
                       info->serial, sizeof(info->serial));
    }
    info->media_present = find_media_child(service, info->bsd, sizeof(info->bsd));

    /* 去掉整盘节点（如 disk4s1）的分区后缀；注意 "disk" 本身含 s */
    if (strncmp(info->bsd, "disk", 4) == 0) {
        char *suffix = strchr(info->bsd + 4, 's');
        if (suffix) {
            int digits = 1;
            for (char *c = suffix + 1; *c; c++) {
                if (*c < '0' || *c > '9') { digits = 0; break; }
            }
            if (digits) *suffix = '\0';
        }
    }

    for (int i = 0; i < 2; i++) {
        char *s = i == 0 ? info->vendor : info->product;
        size_t len = strlen(s);
        while (len > 0 && (s[len - 1] == ' ' || s[len - 1] == '\t')) s[--len] = '\0';
    }
}

void cd_drives_rescan(void)
{
    for (int i = 0; i < g_drive_count; i++) {
        if (g_drives[i].service) IOObjectRelease(g_drives[i].service);
        g_drives[i].service = 0;
    }
    g_drive_count = 0;

    const char *classes[] = { "IOCompactDiscServices", "IODVDServices" };
    for (size_t c = 0; c < sizeof(classes) / sizeof(classes[0]); c++) {
        CFMutableDictionaryRef matching = IOServiceMatching(classes[c]);
        if (!matching) continue;

        io_iterator_t iterator = 0;
        if (IOServiceGetMatchingServices(kIOMasterPortDefault, matching, &iterator) != KERN_SUCCESS) {
            continue;
        }

        io_service_t service;
        while ((service = IOIteratorNext(iterator))) {
            uint64_t unit = parent_registry_id(service);
            int duplicate = 0;
            for (int i = 0; i < g_drive_count; i++) {
                if (unit != 0 && g_drives[i].unit_id == unit) { duplicate = 1; break; }
            }
            if (duplicate || g_drive_count >= MAX_DRIVES) {
                IOObjectRelease(service);
                continue;
            }
            drive_entry *entry = &g_drives[g_drive_count];
            entry->service = service;
            entry->unit_id = unit;
            read_drive_properties(service, &entry->info);
            g_drive_count++;
        }
        IOObjectRelease(iterator);
    }
    g_scanned = 1;
}

int cd_drive_count(void)
{
    if (!g_scanned) cd_drives_rescan();
    return g_drive_count;
}

int cd_drive_info_get(int index, cd_drive_info *out)
{
    if (!g_scanned) cd_drives_rescan();
    if (index < 0 || index >= g_drive_count) return CD_ERR_NO_DRIVE;
    *out = g_drives[index].info;
    return CD_OK;
}

int cd_drive_media_present(int index)
{
    if (!g_scanned) cd_drives_rescan();
    return (index >= 0 && index < g_drive_count) ? g_drives[index].info.media_present : 0;
}

const char *cd_drive_vendor(int index)
{
    if (!g_scanned) cd_drives_rescan();
    return (index >= 0 && index < g_drive_count) ? g_drives[index].info.vendor : "";
}

const char *cd_drive_product(int index)
{
    if (!g_scanned) cd_drives_rescan();
    return (index >= 0 && index < g_drive_count) ? g_drives[index].info.product : "";
}

const char *cd_drive_revision(int index)
{
    if (!g_scanned) cd_drives_rescan();
    return (index >= 0 && index < g_drive_count) ? g_drives[index].info.revision : "";
}

const char *cd_drive_bsd(int index)
{
    if (!g_scanned) cd_drives_rescan();
    return (index >= 0 && index < g_drive_count) ? g_drives[index].info.bsd : "";
}

const char *cd_drive_serial(int index)
{
    if (!g_scanned) cd_drives_rescan();
    return (index >= 0 && index < g_drive_count) ? g_drives[index].info.serial : "";
}

/* ------------------------------------------------------------------ */
/* 打开 / 关闭                                                        */
/* ------------------------------------------------------------------ */

int cd_is_open(void) { return g_fd >= 0 ? 1 : 0; }

void cd_close(void)
{
    if (g_fd >= 0) {
        close(g_fd);
        g_fd = -1;
    }
    g_bsd[0] = '\0';
}

int cd_open(int index)
{
    if (!g_scanned) cd_drives_rescan();
    if (index < 0 || index >= g_drive_count) {
        set_error("没有第 %d 台光驱", index + 1);
        return CD_ERR_NO_DRIVE;
    }

    cd_close();

    const char *bsd = g_drives[index].info.bsd;
    if (bsd[0] == '\0') {
        set_error("光驱里没有光盘");
        return CD_ERR_NO_MEDIA;
    }

    char path[64];
    snprintf(path, sizeof(path), "/dev/r%s", bsd);
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        snprintf(path, sizeof(path), "/dev/%s", bsd);
        fd = open(path, O_RDONLY);
    }
    if (fd < 0) {
        set_error("无法打开 %s：%s", path, strerror(errno));
        return CD_ERR_IO;
    }

    g_fd = fd;
    snprintf(g_bsd, sizeof(g_bsd), "%s", bsd);
    g_last_error[0] = '\0';
    return CD_OK;
}

int cd_test_ready(int *media_present)
{
    if (g_fd < 0) {
        *media_present = 0;
        return CD_ERR_NOT_OPEN;
    }
    *media_present = 1;
    return CD_OK;
}

/* ------------------------------------------------------------------ */
/* TOC（IOCDMedia 属性）                                              */
/* ------------------------------------------------------------------ */

/* 在子对象里递归查找 "TOC" 属性 */
static CFTypeRef copy_toc_from_children(io_registry_entry_t entry, int depth)
{
    if (depth > 4) return NULL;

    CFTypeRef value = IORegistryEntryCreateCFProperty(entry, CFSTR(kIOCDMediaTOCKey),
                                                      kCFAllocatorDefault, 0);
    if (value) return value;

    io_iterator_t it = 0;
    if (IORegistryEntryGetChildIterator(entry, kIOServicePlane, &it) != KERN_SUCCESS) {
        return NULL;
    }
    io_object_t child;
    while ((child = IOIteratorNext(it))) {
        CFTypeRef found = copy_toc_from_children(child, depth + 1);
        IOObjectRelease(child);
        if (found) {
            IOObjectRelease(it);
            return found;
        }
    }
    IOObjectRelease(it);
    return NULL;
}

static int msf_to_lba(int m, int s, int f)
{
    int lba = ((m * 60) + s) * 75 + f - 150;
    return lba < 0 ? 0 : lba;
}

/* 解析 CDTOC 二进制数据（11 字节描述符），供读取与自测共用 */
int cd_parse_toc(const uint8_t *bytes, size_t byteCount, cd_toc *out)
{
    memset(out, 0, sizeof(*out));

    if (!bytes || byteCount < 4) {
        set_error("TOC 数据为空");
        return CD_ERR_NO_TOC;
    }

    /* CDTOC: length(大端, 不含自身) + sessionFirst + sessionLast + 11 字节描述符 */
    size_t declared = ((size_t)bytes[0] << 8) | bytes[1];
    size_t total = declared + 2;
    if (total > byteCount) total = byteCount;

    const size_t descriptorSize = sizeof(CDTOCDescriptor); /* 11 */
    size_t count = (total >= 4) ? (total - 4) / descriptorSize : 0;

    int starts[CD_MAX_TRACKS + 1];
    int audio[CD_MAX_TRACKS + 1];
    int present[CD_MAX_TRACKS + 1];
    memset(starts, 0, sizeof(starts));
    memset(audio, 0, sizeof(audio));
    memset(present, 0, sizeof(present));

    int leadout = 0;
    int firstTrack = 0, lastTrack = 0;

    for (size_t i = 0; i < count; i++) {
        const UInt8 *d = bytes + 4 + i * descriptorSize;
        int point = d[3];
        int control = d[1] & 0x0F;
        int lba = msf_to_lba(d[4], d[5], d[6]);

        if (point == 0xA2) {
            leadout = lba;
        } else if (point >= 1 && point <= CD_MAX_TRACKS) {
            present[point] = 1;
            starts[point] = lba;
            audio[point] = (control & 0x04) ? 0 : 1;
            if (firstTrack == 0 || point < firstTrack) firstTrack = point;
            if (point > lastTrack) lastTrack = point;
        }
    }

    if (lastTrack < 1 || leadout <= 0) {
        set_error("TOC 中没有有效的音轨信息");
        return CD_ERR_NO_TOC;
    }

    out->first_track = firstTrack;
    out->last_track = lastTrack;
    out->leadout_lba = leadout;
    out->count = 0;

    for (int track = firstTrack; track <= lastTrack; track++) {
        if (!present[track]) continue;
        int start = starts[track];
        int end = leadout - 1;
        for (int next = track + 1; next <= lastTrack; next++) {
            if (present[next]) { end = starts[next] - 1; break; }
        }
        if (end < start) end = start;

        out->numbers[out->count]   = track;
        out->start_lba[out->count] = start;
        out->end_lba[out->count]   = end;
        out->is_audio[out->count]  = audio[track];
        out->count++;
    }

    return out->count > 0 ? CD_OK : CD_ERR_NO_TOC;
}

int cd_read_toc(cd_toc *out)
{
    memset(out, 0, sizeof(*out));

    if (g_fd < 0) {
        set_error("光驱未打开");
        return CD_ERR_NOT_OPEN;
    }

    /* 通过 BSD 名找到对应的 IOCDMedia */
    CFMutableDictionaryRef matching = IOBSDNameMatching(kIOMasterPortDefault, 0, g_bsd);
    io_service_t media = matching ? IOServiceGetMatchingService(kIOMasterPortDefault, matching) : 0;

    CFTypeRef data = NULL;
    if (media) {
        data = IORegistryEntryCreateCFProperty(media, CFSTR(kIOCDMediaTOCKey),
                                               kCFAllocatorDefault, 0);
        IOObjectRelease(media);
    }

    if (!data) {
        /* 退回到光驱服务向下查找 */
        for (int i = 0; i < g_drive_count && !data; i++) {
            if (g_drives[i].service) {
                data = copy_toc_from_children(g_drives[i].service, 0);
            }
        }
    }

    if (!data || CFGetTypeID(data) != CFDataGetTypeID()) {
        if (data) CFRelease(data);
        set_error("无法取得光盘 TOC（可能不是音频 CD）");
        return CD_ERR_NO_TOC;
    }

    CFDataRef tocData = (CFDataRef)data;
    const UInt8 *bytes = CFDataGetBytePtr(tocData);
    CFIndex byteCount = CFDataGetLength(tocData);

    int status = cd_parse_toc(bytes, (size_t)(byteCount > 0 ? byteCount : 0), out);
    CFRelease(data);
    return status;
}

int cd_toc_count(const cd_toc *toc)              { return toc ? toc->count : 0; }
int cd_toc_number(const cd_toc *toc, int index)  { return (toc && index >= 0 && index < toc->count) ? toc->numbers[index] : 0; }
int cd_toc_start(const cd_toc *toc, int index)   { return (toc && index >= 0 && index < toc->count) ? toc->start_lba[index] : 0; }
int cd_toc_end(const cd_toc *toc, int index)     { return (toc && index >= 0 && index < toc->count) ? toc->end_lba[index] : 0; }
int cd_toc_is_audio(const cd_toc *toc, int index){ return (toc && index >= 0 && index < toc->count) ? toc->is_audio[index] : 0; }
int cd_toc_leadout(const cd_toc *toc)            { return toc ? toc->leadout_lba : 0; }

/* ------------------------------------------------------------------ */
/* 倍速                                                               */
/* ------------------------------------------------------------------ */

static int raw_set_speed_value(int value)
{
    /* 先按 libcdio 的用法直接传值 */
    if (ioctl(g_fd, DKIOCCDSETSPEED, (unsigned long)value) == 0) return 0;

    /* 某些驱动实现按指针取值 */
    uint16_t speed = (uint16_t)value;
    if (ioctl(g_fd, DKIOCCDSETSPEED, &speed) == 0) return 0;

    return -1;
}

int cd_set_speed(int kbps)
{
    if (g_fd < 0) {
        set_error("光驱未打开");
        return CD_ERR_NOT_OPEN;
    }

    int value = (kbps <= 0) ? 0xFFFF : kbps;

    if (raw_set_speed_value(value) == 0) return CD_OK;

    /* 有的实现以“倍速”为单位（1 = 1x） */
    int multiple = (kbps > 0) ? (kbps / 176) : 0xFFFF;
    if (multiple > 0 && raw_set_speed_value(multiple) == 0) return CD_OK;

    set_error("设置光驱速度失败：%s", strerror(errno));
    return CD_ERR_IO;
}

int cd_get_speed(void)
{
    if (g_fd < 0) return -1;

    int value = ioctl(g_fd, DKIOCCDGETSPEED, 0);
    if (value > 0) return value & 0xFFFF;

    uint16_t speed = 0;
    if (ioctl(g_fd, DKIOCCDGETSPEED, &speed) == 0 && speed > 0) {
        return (int)speed;
    }
    return -1;
}

/* ------------------------------------------------------------------ */
/* 音频读取                                                           */
/* ------------------------------------------------------------------ */

int cd_read_audio(uint32_t lba, int sectors, uint8_t *buffer, int buffer_size,
                  int *bad_sectors, int *c2_enabled, uint8_t *bad_map)
{
    if (bad_sectors) *bad_sectors = 0;
    if (c2_enabled) *c2_enabled = 0;
    if (bad_map) memset(bad_map, 0, (size_t)(sectors > 0 ? sectors : 0));

    if (g_fd < 0) {
        set_error("光驱未打开");
        return CD_ERR_NOT_OPEN;
    }
    if (sectors <= 0) {
        set_error("读取扇区数非法：%d", sectors);
        return CD_ERR_ARG;
    }

    size_t want = (size_t)sectors * (size_t)CD_SECTOR_RAW;
    if ((size_t)buffer_size < want) {
        set_error("接收缓冲区太小");
        return CD_ERR_ARG;
    }

    memset(buffer, 0, want);

    dk_cd_read_t request;
    memset(&request, 0, sizeof(request));
    request.offset       = (uint64_t)lba * (uint64_t)CD_SECTOR_RAW;
    request.sectorArea   = kCDSectorAreaUser;
    request.sectorType   = kCDSectorTypeCDDA;
    request.buffer       = buffer;
    request.bufferLength = (uint32_t)want;

    if (ioctl(g_fd, DKIOCCDREAD, &request) < 0) {
        set_error("读取 LBA %u 失败：%s", lba, strerror(errno));
        return CD_ERR_READ;
    }

    if ((size_t)request.bufferLength < want) {
        set_error("音频数据不完整：期望 %zu 字节，实际 %u 字节",
                  want, request.bufferLength);
        return CD_ERR_READ;
    }

    return CD_OK;
}
