/*
 * menu-arranque.c - Menú de arranque del Sony PRS-T1 (rama linux-koreader, fase F4).
 *
 * Muestra una imagen de 600x800 (8 bits de gris en crudo, de generar-menu.py) con refresco GC16 y espera una tecla:
 *   ‹ (KEY 105) -> sale con 10 (KOReader)      › (KEY 106) -> sale con 0 (Sony Reader / Android)
 *   sin tecla en <segundos> -> la opción <defecto>.    Cualquier error -> 0 (el que llama arranca Android).
 * Una barra de cuenta atrás se va vaciando con refrescos parciales DU (A2 no se usa en el T1: deja la pantalla en blanco).
 * Solo usa FBIOGET_*, MXCFB_SEND_UPDATE y MXCFB_WAIT_FOR_UPDATE_COMPLETE (nunca 0x37/0x3A/0x3B, ver hola-tinta.c).
 *
 * Uso: menu-arranque <imagen.gray> [segundos=6] [defecto=android|koreader] [fb=/dev/graphics/fb0] [teclas=/dev/input/event0]
 *      menu-arranque --blanco [fb]   (pantalla limpia para apagar: negro, blanco, negro, blanco; GC16 completo)
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/input.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

struct mxcfb_rect { uint32_t top, left, width, height; };
struct mxcfb_alt_buffer_data { uint32_t virt_addr, phys_addr, width, height; struct mxcfb_rect alt_update_region; };
struct mxcfb_update_data {
    struct mxcfb_rect update_region;
    uint32_t waveform_mode, update_mode, update_marker;
    int32_t temp;
    uint32_t flags;
    struct mxcfb_alt_buffer_data alt_buffer_data;
};
_Static_assert(sizeof(struct mxcfb_update_data) == 68, "la estructura de Sony mide 68 bytes");
#define MXCFB_SEND_UPDATE               0x4044462Eu
#define MXCFB_WAIT_FOR_UPDATE_COMPLETE  0x4004462Fu
#define WF_DU 1
#define WF_GC16 2
#define TEMP_USE_AMBIENT 0x1000

#define W 600
#define H 800
#define BX0 60   /* barra: debe coincidir con BARRA de generar-menu.py */
#define BY0 700
#define BX1 540
#define BY1 724
#define OPC_KO_Y 230   /* recuadros de las opciones (y de arriba; 150 de alto, x 40..560) */
#define OPC_AN_Y 430

enum { ANDROID = 0, KOREADER = 10 };

static uint8_t *fbmem;
static struct fb_var_screeninfo vi;
static struct fb_fix_screeninfo fi;
static int fbfd = -1;
static uint32_t marca = 2000;

static void pon(unsigned x, unsigned y, uint8_t g) {
    if (x >= vi.xres || y >= vi.yres) return;
    uint8_t *p = fbmem + (size_t)(y + vi.yoffset) * fi.line_length + (size_t)(x + vi.xoffset) * (vi.bits_per_pixel / 8);
    switch (vi.bits_per_pixel) {
    case 8:  *p = g; break;
    case 16: { uint16_t v = (uint16_t)(((g >> 3) << 11) | ((g >> 2) << 5) | (g >> 3)); memcpy(p, &v, 2); } break;
    case 32: { uint32_t v = 0xFF000000u | (g << 16) | (g << 8) | g; memcpy(p, &v, 4); } break;
    }
}

static uint8_t lee(unsigned x, unsigned y) {   /* solo 16 bpp (lo que usa el T1); para invertir zonas */
    uint8_t *p = fbmem + (size_t)(y + vi.yoffset) * fi.line_length + (size_t)(x + vi.xoffset) * (vi.bits_per_pixel / 8);
    if (vi.bits_per_pixel == 16) { uint16_t v; memcpy(&v, p, 2); return (uint8_t)((v >> 11) << 3); }
    if (vi.bits_per_pixel == 8) return *p;
    return p[0];
}

static void refresca(unsigned x, unsigned y, unsigned w, unsigned h, uint32_t wf, uint32_t completo) {
    struct mxcfb_update_data u;
    memset(&u, 0, sizeof u);
    u.update_region.top = y; u.update_region.left = x; u.update_region.width = w; u.update_region.height = h;
    u.waveform_mode = wf; u.update_mode = completo; u.update_marker = ++marca; u.temp = TEMP_USE_AMBIENT;
    if (ioctl(fbfd, MXCFB_SEND_UPDATE, &u) == 0) {
        uint32_t m = marca;
        ioctl(fbfd, MXCFB_WAIT_FOR_UPDATE_COMPLETE, &m);
    } else {
        fprintf(stderr, "menu: SEND_UPDATE: %s\n", strerror(errno));
    }
}

static long ms_ahora(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}

static void barra(unsigned hasta) {   /* negro de BX0 a hasta, blanco el resto */
    for (unsigned y = BY0; y < BY1; y++)
        for (unsigned x = BX0; x < BX1; x++) pon(x, y, x < hasta ? 0 : 255);
}

static void invierte(unsigned y0) {
    for (unsigned y = y0; y < y0 + 150; y++)
        for (unsigned x = 40; x < W - 40; x++) pon(x, y, (uint8_t)(255 - lee(x, y)));
    refresca(40, y0, W - 80, 150, WF_DU, 0);
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "uso: %s imagen.gray|--blanco [segundos] [defecto] [fb] [teclas]\n", argv[0]); return ANDROID; }
    if (strcmp(argv[1], "--blanco") == 0) {
        /* Deja la pantalla limpia antes de apagar. Sirve en cualquier rotación. Una sola pasada a blanco dejaba sombra de
           la imagen anterior (logo de KOReader); probado el 2026-12-07 (kb/ESTADO.md, pruebas/limpiar-tinta.c): negro y
           blanco la deja muy tenue; negro-blanco-negro-blanco, limpia. Cada pasada GC16 completa tarda ~0,9 s. */
        fbfd = open(argc > 2 ? argv[2] : "/dev/graphics/fb0", O_RDWR);
        if (fbfd < 0 || ioctl(fbfd, FBIOGET_VSCREENINFO, &vi) || ioctl(fbfd, FBIOGET_FSCREENINFO, &fi)) { perror("menu: fb"); return 1; }
        fbmem = mmap(0, fi.smem_len, PROT_READ | PROT_WRITE, MAP_SHARED, fbfd, 0);
        if (fbmem == MAP_FAILED) { perror("menu: mmap"); return 1; }
        for (int i = 0; i < 4; i++) {   /* negro, blanco, negro, blanco */
            uint8_t g = (i % 2) ? 255 : 0;
            for (unsigned y = 0; y < vi.yres; y++)
                for (unsigned x = 0; x < vi.xres; x++) pon(x, y, g);
            refresca(0, 0, vi.xres, vi.yres, WF_GC16, 1);
        }
        fprintf(stderr, "menu: pantalla limpia (negro-blanco x2; %ux%u, yoffset=%u)\n", vi.xres, vi.yres, vi.yoffset);
        return 0;
    }
    int segundos = argc > 2 ? atoi(argv[2]) : 6;
    int defecto = (argc > 3 && strcmp(argv[3], "koreader") == 0) ? KOREADER : ANDROID;
    const char *fbdev = argc > 4 ? argv[4] : "/dev/graphics/fb0";
    const char *kbdev = argc > 5 ? argv[5] : "/dev/input/event0";
    if (segundos < 1 || segundos > 60) segundos = 6;

    static uint8_t img[W * H];
    FILE *f = fopen(argv[1], "rb");
    if (!f || fread(img, 1, sizeof img, f) != sizeof img) { fprintf(stderr, "menu: no puedo leer %s\n", argv[1]); return ANDROID; }
    fclose(f);

    fbfd = open(fbdev, O_RDWR);
    if (fbfd < 0 || ioctl(fbfd, FBIOGET_VSCREENINFO, &vi) || ioctl(fbfd, FBIOGET_FSCREENINFO, &fi)) {
        fprintf(stderr, "menu: framebuffer %s: %s\n", fbdev, strerror(errno)); return ANDROID;
    }
    fprintf(stderr, "menu: fb inicial %ux%u bpp=%u rotate=%u yoffset=%u\n", vi.xres, vi.yres, vi.bits_per_pixel, vi.rotate, vi.yoffset);
    if (vi.xres != W || vi.yres != H) {
        /* Al arrancar el fb está en 800x600 sin rotar; Android lo pone luego en vertical con rotate=3 (FB_ROTATE_CCW).
           Se hace lo mismo (Android lo volverá a fijar a su gusto si se elige Sony Reader). */
        vi.rotate = FB_ROTATE_CCW;
        vi.xres = W; vi.yres = H;
        vi.xres_virtual = 0; vi.yres_virtual = 0;   /* que el driver calcule los virtuales */
        vi.xoffset = 0; vi.yoffset = 0;
        vi.activate = FB_ACTIVATE_NOW | FB_ACTIVATE_FORCE;
        if (ioctl(fbfd, FBIOPUT_VSCREENINFO, &vi)) fprintf(stderr, "menu: FBIOPUT_VSCREENINFO: %s\n", strerror(errno));
        if (ioctl(fbfd, FBIOGET_VSCREENINFO, &vi) || ioctl(fbfd, FBIOGET_FSCREENINFO, &fi)) { perror("menu: FBIOGET"); return ANDROID; }
        fprintf(stderr, "menu: fb rotado %ux%u (virtual %ux%u) bpp=%u rotate=%u line_length=%u\n", vi.xres, vi.yres,
                vi.xres_virtual, vi.yres_virtual, vi.bits_per_pixel, vi.rotate, fi.line_length);
    }
    if (vi.xres != W || vi.yres != H) { fprintf(stderr, "menu: resolución %ux%u inesperada\n", vi.xres, vi.yres); return ANDROID; }
    fbmem = mmap(0, fi.smem_len, PROT_READ | PROT_WRITE, MAP_SHARED, fbfd, 0);
    if (fbmem == MAP_FAILED) { perror("menu: mmap"); return ANDROID; }
    fprintf(stderr, "menu: fb %ux%u bpp=%u yoffset=%u\n", vi.xres, vi.yres, vi.bits_per_pixel, vi.yoffset);

    int kb = open(kbdev, O_RDONLY | O_NONBLOCK);
    if (kb < 0) { fprintf(stderr, "menu: %s: %s\n", kbdev, strerror(errno)); return ANDROID; }
    struct input_event ev;
    while (read(kb, &ev, sizeof ev) == sizeof ev) {}   /* descarta pulsaciones anteriores */

    for (unsigned y = 0; y < H; y++)
        for (unsigned x = 0; x < W; x++) pon(x, y, img[y * W + x]);
    barra(BX1);
    refresca(0, 0, W, H, WF_GC16, 1);

    long inicio = ms_ahora(), total = segundos * 1000L;
    unsigned ultima = BX1;
    int eleccion = defecto;
    const char *motivo = "tiempo";
    for (;;) {
        long pasado = ms_ahora() - inicio;
        if (pasado >= total) break;
        unsigned hasta = BX0 + (unsigned)((BX1 - BX0) * (total - pasado) / total);
        if (ultima - hasta >= 24) {   /* refresca la barra a saltos (DU) */
            barra(hasta);
            refresca(hasta, BY0, ultima - hasta, BY1 - BY0, WF_DU, 0);
            ultima = hasta;
        }
        struct pollfd p = { .fd = kb, .events = POLLIN };
        if (poll(&p, 1, 200) > 0) {
            while (read(kb, &ev, sizeof ev) == sizeof ev) {
                if (ev.type != EV_KEY || ev.value != 1) continue;
                if (ev.code == 105) { eleccion = KOREADER; motivo = "tecla ‹"; goto fin; }
                if (ev.code == 106) { eleccion = ANDROID; motivo = "tecla ›"; goto fin; }
            }
        }
    }
fin:
    invierte(eleccion == KOREADER ? OPC_KO_Y : OPC_AN_Y);
    fprintf(stderr, "menu: elección %s (%s)\n", eleccion == KOREADER ? "KOReader" : "Android", motivo);
    printf("%s\n", eleccion == KOREADER ? "koreader" : "android");
    munmap(fbmem, fi.smem_len);
    close(fbfd);
    close(kb);
    return eleccion;
}
