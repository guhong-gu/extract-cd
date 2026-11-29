/*
 * cd_drive.h — macOS 光驱直读层
 *
 * 通过 IOKit 与 /dev/rdiskN 的 CD ioctl 完成：
 *   - IOCDMedia "TOC" 属性   读取轨道目录
 *   - DKIOCCDSETSPEED        设置读取倍速（真正的光驱转速控制）
 *   - DKIOCCDREAD            读取 CD-DA 音频扇区（2352 字节）
 *
 * 只读打开，不需要卸载系统挂载的卷，也不需要独占光驱。
 */
#ifndef CD_DRIVE_H
#define CD_DRIVE_H

#include <stdint.h>
#include <stddef.h>

#define CD_MAX_TRACKS   100
#define CD_SECTOR_RAW   2352   /* 16bit / 44100Hz / 立体声 = 2352 字节 */
#define CD_C2_BYTES     294    /* 2352 bit 的 C2 错误位图 */

/* 宏常量：Swift 导入为 Int32，与返回类型一致 */
#define CD_OK               0
#define CD_ERR_NO_DRIVE    (-1)
#define CD_ERR_INTERFACE   (-2)
#define CD_ERR_BUSY        (-3)   /* 光盘已挂载或被其他程序独占 */
#define CD_ERR_ACCESS      (-4)
#define CD_ERR_NO_MEDIA    (-5)
#define CD_ERR_READ        (-6)
#define CD_ERR_IO          (-7)
#define CD_ERR_ARG         (-8)
#define CD_ERR_NOT_OPEN    (-9)
#define CD_ERR_NO_TOC     (-10)
#define CD_ERR_UNSUPPORTED (-11)

typedef struct {
    char vendor[64];
    char product[64];
    char revision[32];
    char bsd[16];       /* 例如 disk4，可能为空 */
    char serial[128];
    int  media_present; /* 1 = 有光盘 */
} cd_drive_info;

typedef struct {
    int count;
    int first_track;
    int last_track;
    int leadout_lba;
    int numbers[CD_MAX_TRACKS];
    int start_lba[CD_MAX_TRACKS];
    int end_lba[CD_MAX_TRACKS];   /* 含端点 */
    int is_audio[CD_MAX_TRACKS];  /* 1 = 音频轨 */
} cd_toc;

/* 枚举光驱（不需要独占设备） */
int  cd_drive_count(void);
int  cd_drive_info_get(int index, cd_drive_info *out);
void cd_drives_rescan(void);

/* 单个字段的便捷访问（返回静态字符串，调用方立即复制） */
int         cd_drive_media_present(int index);
const char *cd_drive_vendor(int index);
const char *cd_drive_product(int index);
const char *cd_drive_revision(int index);
const char *cd_drive_bsd(int index);
const char *cd_drive_serial(int index);

/* 打开光驱并取得独占访问；返回 CD_OK 或错误码 */
int  cd_open(int index);
void cd_close(void);
int  cd_is_open(void);

/* 读取 TOC；返回 CD_OK 或错误码 */
int  cd_read_toc(cd_toc *out);

/* 解析 CDTOC 二进制数据（用于自测），成功返回 CD_OK */
int  cd_parse_toc(const uint8_t *bytes, size_t byteCount, cd_toc *out);

/* TOC 条目访问（避免 Swift 处理 C 定长数组） */
int  cd_toc_count(const cd_toc *toc);
int  cd_toc_number(const cd_toc *toc, int index);
int  cd_toc_start(const cd_toc *toc, int index);
int  cd_toc_end(const cd_toc *toc, int index);
int  cd_toc_is_audio(const cd_toc *toc, int index);
int  cd_toc_leadout(const cd_toc *toc);

/* 设置读取倍速：kbps 为千字节/秒，1 倍速 = 176 KB/s；0 表示最大 */
int  cd_set_speed(int kbps);

/* 读取当前报告的速度（KB/s），失败返回 -1 */
int  cd_get_speed(void);

/* 探测是否有盘：返回 CD_OK 时 *media_present 表示是否有光盘 */
int  cd_test_ready(int *media_present);

/*
 * 读取音频扇区。buf 需要能容纳 sectors * (CD_SECTOR_RAW + CD_C2_BYTES)。
 * 返回 CD_OK 时：
 *   *bad_sectors  该批次中报错的扇区数（直读路径暂未启用 C2）
 *   *c2_enabled   1 表示数据里含 C2 位图（目前恒为 0）
 */
int  cd_read_audio(uint32_t lba, int sectors, uint8_t *buf, int buf_size,
                   int *bad_sectors, int *c2_enabled, uint8_t *bad_map);

/* 最近一次错误的可读描述（用于日志） */
const char *cd_last_error(void);

#endif /* CD_DRIVE_H */
