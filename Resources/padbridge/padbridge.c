// Padbridge v2.0 — Ultra-low-latency macOS USB bridge for wired Xbox GIP controllers.
//
// Improvements:
//   - 8 in-flight async libusb IN transfers (zero polling gaps, sub-millisecond edge delivery)
//   - Universal GIP controller discovery (PowerA, PDP, Razer, Turtle Beach, GameSir,
//     8BitDo, Hyperkin, Hori, Microsoft, and any class 0xFF / subclass 0x47 / proto 0xD0 pad)
//   - Dedicated coalescing EP_OUT pthread (40 ms rumble cooldown) so rapid button spam
//     can never stall or drop input reads
//   - Immediate push-on-change UDP delivery to xinput1_4.dll (127.0.0.1:47800)
//   - Optional 3.5 mm controller headset audio (`audio` CLI argument)
#include <libusb.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#define EP_OUT 0x01
#define EP_IN  0x81
#define EP_AUDIO_OUT 0x08
#define IN_TRANSFERS 8
#define RUMBLE_COOLDOWN_MS 40
#define PADBRIDGE_PORT 47800

typedef struct __attribute__((packed)) {
    uint16_t buttons;
    uint8_t  lt;
    uint8_t  rt;
    int16_t  lx;
    int16_t  ly;
    int16_t  rx;
    int16_t  ry;
} xinput_pad_t;

static volatile sig_atomic_t g_running = 1;
static volatile sig_atomic_t g_unplugged = 0;
static volatile sig_atomic_t g_led_reasserted = 0;
static void on_sig(int s) { (void)s; g_running = 0; }

static long long now_ms(void) {
    struct timeval t;
    gettimeofday(&t, NULL);
    return t.tv_sec * 1000LL + t.tv_usec / 1000;
}

static libusb_device_handle *g_dev = NULL;
static int g_udp = -1;

static pthread_mutex_t g_state_mu = PTHREAD_MUTEX_INITIALIZER;
static xinput_pad_t g_pad;
static struct sockaddr_in g_game_addr;
static int g_has_game = 0;
static long long g_last_game_ms = 0;
static int g_seen_game = 0;

// Dedicated EP_OUT queue (rumble + GIP ACKs) so button reads never block.
static pthread_mutex_t g_out_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  g_out_cv = PTHREAD_COND_INITIALIZER;
static uint8_t  g_seq = 1;
static uint16_t g_want_low = 0, g_want_high = 0;
static uint16_t g_sent_low = 0, g_sent_high = 0;
static int      g_rumble_dirty = 0;
static int      g_rumble_scale = 100; // 0..100% user vibration strength
static long long g_last_rumble_ms = 0;
static long long g_test_off_ms = 0;   // auto-stop timestamp for Test Vibration pulses

#define ACK_CAP 32
static uint8_t g_acks[ACK_CAP][13];
static int g_ack_head = 0, g_ack_tail = 0;

// Optional headphone audio state (active only when invoked with `audio`).
static int g_audio_on = 0;
static int g_audio_pending = 0;
static int g_gain = 50, g_wide = 0, g_bass = 0, g_treble = 0, g_have = 0, g_rp = 0;
static float g_lowb[2], g_lowt[2], g_room[2][1024];
static uint8_t g_aseq = 0, g_ring[65536], g_abuf[6][8 * 198];

static void queue_ack(const uint8_t *d) {
    pthread_mutex_lock(&g_out_mu);
    int next = (g_ack_head + 1) % ACK_CAP;
    if (next != g_ack_tail) {
        uint8_t *q = g_acks[g_ack_head];
        uint8_t o = 0x20 | (d[1] & 0x0f);
        q[0] = 0x01; q[1] = o; q[2] = d[2]; q[3] = 0x09; q[4] = 0x00;
        q[5] = d[0]; q[6] = o; q[7] = d[3];
        memset(q + 8, 0, 5);
        g_ack_head = next;
        pthread_cond_signal(&g_out_cv);
    }
    pthread_mutex_unlock(&g_out_mu);
}

static void queue_rumble_ex(uint16_t low, uint16_t high, int force) {
    pthread_mutex_lock(&g_out_mu);
    uint16_t sl = (uint16_t)((uint32_t)low * (uint32_t)g_rumble_scale / 100U);
    uint16_t sh = (uint16_t)((uint32_t)high * (uint32_t)g_rumble_scale / 100U);
    if (force || sl != g_want_low || sh != g_want_high) {
        g_want_low = sl;
        g_want_high = sh;
        g_rumble_dirty = 1;
        pthread_cond_signal(&g_out_cv);
    }
    pthread_mutex_unlock(&g_out_mu);
}

static void queue_rumble(uint16_t low, uint16_t high) {
    queue_rumble_ex(low, high, 0);
}

enum { PROTO_GIP = 0, PROTO_X360 = 1 };
static int     g_proto = PROTO_GIP;
static int     g_iface = 0;
static uint8_t g_ep_in = 0x81;
static uint8_t g_ep_out = 0x01;
static int     g_audio_iface = 1;
static int     g_audio_alt = 1;
static uint8_t g_audio_ep_out = 0x08;
static int     g_has_audio_ep = 0;

static void usb_send_out(uint8_t *d, int len) {
    int n = 0;
    libusb_interrupt_transfer(g_dev, g_ep_out, d, len, &n, 60);
}

static void *out_thread(void *arg) {
    (void)arg;
    while (g_running) {
        uint8_t ack[13];
        int has_ack = 0;
        uint8_t rpkt[13];
        int rpkt_len = 0;
        int send_rumble = 0;

        pthread_mutex_lock(&g_out_mu);
        long long now = now_ms();

        if (g_ack_tail != g_ack_head && g_proto == PROTO_GIP) {
            memcpy(ack, g_acks[g_ack_tail], 13);
            g_ack_tail = (g_ack_tail + 1) % ACK_CAP;
            has_ack = 1;
        } else if (g_rumble_dirty) {
            long long elapsed = now - g_last_rumble_ms;
            if (elapsed >= RUMBLE_COOLDOWN_MS || (g_want_low == 0 && g_want_high == 0)) {
                if (g_proto == PROTO_X360) {
                    // Xbox 360 / XInput 8-byte rumble report
                    uint8_t p[8] = {0x00, 0x08, 0x00,
                                    (uint8_t)(g_want_low >> 8),
                                    (uint8_t)(g_want_high >> 8),
                                    0x00, 0x00, 0x00};
                    memcpy(rpkt, p, 8);
                    rpkt_len = 8;
                } else {
                    // Xbox One / Series GIP 13-byte rumble report
                    uint8_t lo = (uint8_t)(g_want_low * 100 / 65535);
                    uint8_t hi = (uint8_t)(g_want_high * 100 / 65535);
                    uint8_t p[13] = {0x09, 0x00, g_seq++, 0x09, 0x00, 0x0F, 0, 0, lo, hi, 0x64, 0x00, 0x00};
                    memcpy(rpkt, p, 13);
                    rpkt_len = 13;
                }
                g_sent_low = g_want_low;
                g_sent_high = g_want_high;
                g_rumble_dirty = 0;
                g_last_rumble_ms = now;
                send_rumble = 1;
            }
        }

        if (!has_ack && !send_rumble && g_running) {
            struct timespec ts;
            struct timeval tv;
            gettimeofday(&tv, NULL);
            long add_ms = g_rumble_dirty ? 8 : 50;
            ts.tv_sec = tv.tv_sec;
            ts.tv_nsec = (tv.tv_usec + add_ms * 1000L) * 1000L;
            if (ts.tv_nsec >= 1000000000L) {
                ts.tv_sec += 1;
                ts.tv_nsec -= 1000000000L;
            }
            pthread_cond_timedwait(&g_out_cv, &g_out_mu, &ts);
        }
        pthread_mutex_unlock(&g_out_mu);

        if (has_ack) usb_send_out(ack, 13);
        if (send_rumble) usb_send_out(rpkt, rpkt_len);

        long long t = now_ms();
        pthread_mutex_lock(&g_out_mu);
        long long test_off = g_test_off_ms;
        if (test_off > 0 && t >= test_off) {
            g_test_off_ms = 0;
            g_want_low = 0;
            g_want_high = 0;
            g_rumble_dirty = 1;
        }
        pthread_mutex_unlock(&g_out_mu);

        pthread_mutex_lock(&g_state_mu);
        long long lg = g_last_game_ms;
        pthread_mutex_unlock(&g_state_mu);
        if ((g_sent_low || g_sent_high) && lg > 0 && (t - lg) > 500 && test_off == 0) {
            queue_rumble(0, 0);
        }
    }
    if (g_proto == PROTO_X360) {
        uint8_t zero[8] = {0x00, 0x08, 0x00, 0, 0, 0, 0, 0};
        usb_send_out(zero, 8);
    } else {
        uint8_t zero[13] = {0x09, 0x00, g_seq++, 0x09, 0x00, 0x0F, 0, 0, 0, 0, 0x64, 0x00, 0x00};
        usb_send_out(zero, 13);
    }
    return NULL;
}

static void push_pad_to_game(const xinput_pad_t *pad) {
    struct sockaddr_in dst;
    int send = 0;
    pthread_mutex_lock(&g_state_mu);
    if (g_has_game && (now_ms() - g_last_game_ms) < 2500) {
        dst = g_game_addr;
        send = 1;
    }
    pthread_mutex_unlock(&g_state_mu);
    if (send && g_udp >= 0) {
        sendto(g_udp, pad, sizeof(*pad), MSG_DONTWAIT, (struct sockaddr *)&dst, sizeof(dst));
    }
}

static void *udp_thread(void *arg) {
    (void)arg;
    while (g_running) {
        fd_set rfds;
        FD_ZERO(&rfds);
        FD_SET(g_udp, &rfds);
        struct timeval tv = {0, 50000};
        int rc = select(g_udp + 1, &rfds, NULL, NULL, &tv);
        if (rc <= 0) continue;

        uint16_t m[4];
        struct sockaddr_in from;
        socklen_t fl = sizeof(from);
        ssize_t got;
        while ((got = recvfrom(g_udp, m, sizeof(m), MSG_DONTWAIT, (struct sockaddr *)&from, &fl)) > 0) {
            if (got == 5 || got == 6) {
                uint8_t *c = (uint8_t *)m;
                if (c[0] == 2) {
                    g_gain = c[1] > 150 ? 150 : c[1];
                    g_wide = c[2];
                    g_bass = c[3] > 100 ? 100 : c[3];
                    g_treble = c[4] > 100 ? 100 : c[4];
                    if (got == 6) {
                        int sc = c[5] > 100 ? 100 : c[5];
                        pthread_mutex_lock(&g_out_mu);
                        g_rumble_scale = sc;
                        pthread_mutex_unlock(&g_out_mu);
                    }
                }
                fl = sizeof(from);
                continue;
            }
            xinput_pad_t snap;
            pthread_mutex_lock(&g_state_mu);
            snap = g_pad;
            if (got == 4) {
                g_game_addr = from;
                g_has_game = 1;
                g_last_game_ms = now_ms();
                if (!g_seen_game) {
                    puts("Game connected.");
                    g_seen_game = 1;
                }
            }
            pthread_mutex_unlock(&g_state_mu);

            if (got == 1) {
                if (*(uint8_t *)m == 1) {
                    // Always retrigger a crisp 220 ms test pulse (safe to spam press!).
                    pthread_mutex_lock(&g_out_mu);
                    g_test_off_ms = now_ms() + 220;
                    pthread_mutex_unlock(&g_out_mu);
                    queue_rumble_ex(52000, 42000, 1);
                }
                sendto(g_udp, &snap, sizeof(snap), MSG_DONTWAIT, (struct sockaddr *)&from, fl);
            } else if (got == 4) {
                sendto(g_udp, &snap, sizeof(snap), MSG_DONTWAIT, (struct sockaddr *)&from, fl);
                pthread_mutex_lock(&g_out_mu);
                if (m[0] || m[1]) g_test_off_ms = 0;
                pthread_mutex_unlock(&g_out_mu);
                queue_rumble(m[0], m[1]);
            }
            fl = sizeof(from);
        }
    }
    return NULL;
}

static void pull_audio(void) {
    uint8_t in[4096];
    int n;
    while ((n = (int)read(0, in, sizeof(in))) > 0) {
        if (g_have + n > 19200) {
            int drop = (g_have + n - 9600) & ~3;
            if (drop > g_have) drop = g_have & ~3;
            memmove(g_ring, g_ring + drop, (size_t)(g_have - drop));
            g_have -= drop;
        }
        memcpy(g_ring + g_have, in, (size_t)n);
        g_have += n;
    }
}

static int clip16(int v) { return v > 32767 ? 32767 : v < -32768 ? -32768 : v; }

static void fill_audio(uint8_t *buf) {
    for (int p = 0; p < 8; p++) {
        uint8_t *q = buf + p * 198;
        if (!++g_aseq) g_aseq = 1;
        uint8_t hdr[6] = {0x60, 0x21, g_aseq, 0xC0, 0x81, 0x00};
        memcpy(q, hdr, 6);
        pull_audio();
        int16_t pcm[96] = {0};
        if (g_have >= 192) {
            memcpy(pcm, g_ring, 192);
            g_have -= 192;
            memmove(g_ring, g_ring + 192, (size_t)g_have);
        }
        for (int i = 0; i < 96; i += 2) {
            float s[2] = {(float)pcm[i], (float)pcm[i + 1]};
            for (int c = 0; c < 2; c++) {
                g_lowb[c] += 0.0194f * (s[c] - g_lowb[c]);
                g_lowt[c] += 0.41f * (s[c] - g_lowt[c]);
                s[c] += g_lowb[c] * g_bass / 100.0f + (s[c] - g_lowt[c]) * g_treble / 100.0f;
            }
            if (g_wide) {
                float mid = (s[0] + s[1]) * 0.5f;
                float side = (s[0] - s[1]) * 0.75f;
                float el = g_room[1][(g_rp - 530) & 1023];
                float er = g_room[0][(g_rp - 770) & 1023];
                g_room[0][g_rp] = s[0];
                g_room[1][g_rp] = s[1];
                g_rp = (g_rp + 1) & 1023;
                s[0] = (mid + side + 0.25f * el) * 0.85f;
                s[1] = (mid - side + 0.25f * er) * 0.85f;
            }
            pcm[i] = (int16_t)clip16((int)(s[0] * g_gain / 100.0f));
            pcm[i + 1] = (int16_t)clip16((int)(s[1] * g_gain / 100.0f));
        }
        memcpy(q + 6, pcm, 192);
    }
}

static void LIBUSB_CALL on_audio_sent(struct libusb_transfer *t) {
    g_audio_pending--;
    if (g_running && t->status != LIBUSB_TRANSFER_NO_DEVICE) {
        fill_audio(t->buffer);
        if (!libusb_submit_transfer(t)) g_audio_pending++;
    }
}

static void drain_init(libusb_device_handle *h, int ms) {
    long long end = now_ms() + ms;
    uint8_t d[64];
    int n = 0;
    while (now_ms() < end) {
        if (!libusb_interrupt_transfer(h, g_ep_in, d, sizeof(d), &n, 20) && n >= 4 &&
            d[0] != 0x20 && (d[1] & 0x10)) {
            uint8_t o = 0x20 | (d[1] & 0x0f);
            uint8_t ack[] = {0x01, o, d[2], 0x09, 0x00, d[0], o, d[3], 0, 0, 0, 0, 0};
            usb_send_out(ack, sizeof(ack));
        }
    }
}

static void audio_start(libusb_device_handle *h) {
    uint8_t hson[] = {0x05, 0x21, g_seq++, 0x01, 0x00};
    uint8_t fmt[]  = {0x08, 0x21, g_seq++, 0x03, 0x02, 0x09, 0x10};
    uint8_t vol[]  = {0x08, 0x21, g_seq++, 0x08, 0x03, 0x04, 0x50, 0x32, 0x64, 0, 0, 0};
    drain_init(h, 800);
    usb_send_out(hson, sizeof(hson));
    drain_init(h, 250);
    usb_send_out(fmt, sizeof(fmt));
    drain_init(h, 400);
    usb_send_out(vol, sizeof(vol));
    drain_init(h, 250);
    if (!g_has_audio_ep ||
        libusb_claim_interface(h, g_audio_iface) ||
        libusb_set_interface_alt_setting(h, g_audio_iface, g_audio_alt)) {
        puts("headphone audio unavailable");
        return;
    }
    fcntl(0, F_SETFL, O_NONBLOCK);
    for (int i = 0; i < 6; i++) {
        struct libusb_transfer *t = libusb_alloc_transfer(8);
        fill_audio(g_abuf[i]);
        libusb_fill_iso_transfer(t, h, g_audio_ep_out, g_abuf[i], 8 * 198, 8, on_audio_sent, NULL, 1000);
        libusb_set_iso_packet_lengths(t, 198);
        if (!libusb_submit_transfer(t)) g_audio_pending++;
    }
    g_audio_on = 1;
}

static void audio_stop(libusb_device_handle *h, libusb_context *ctx) {
    if (!g_audio_on) return;
    for (int i = 0; i < 60 && g_audio_pending > 0; i++) {
        struct timeval tv = {0, 10000};
        libusb_handle_events_timeout(ctx, &tv);
    }
    libusb_set_interface_alt_setting(h, g_audio_iface, 0);
    uint8_t off[] = {0x05, 0x21, g_seq++, 0x01, 0x01};
    usb_send_out(off, sizeof(off));
}

static void LIBUSB_CALL on_in_transfer(struct libusb_transfer *t) {
    if (!g_running || g_unplugged) return;
    if (t->status == LIBUSB_TRANSFER_NO_DEVICE) {
        puts("Controller unplugged — waiting to reconnect...");
        g_unplugged = 1;
        return;
    }
    if (t->status == LIBUSB_TRANSFER_COMPLETED && t->actual_length >= 4) {
        uint8_t *d = t->buffer;
        xinput_pad_t np;
        int got_state = 0;

        if (g_proto == PROTO_X360) {
            // Standard Xbox 360 / XInput 20-byte input report (report type 0x00, len 0x14).
            if (d[0] == 0x00 && d[1] >= 0x14 && t->actual_length >= 14) {
                np.buttons = (uint16_t)(d[2] | (d[3] << 8));
                np.lt = d[4];
                np.rt = d[5];
                memcpy(&np.lx, d + 6, 8);
                got_state = 1;
            }
        } else {
            // Xbox One / Series GIP input report (0x20) + ACK handshake bit.
            if (d[1] & 0x10) {
                queue_ack(d);
            }
            if (d[0] == 0x20 && t->actual_length >= 18) {
                if (!g_led_reasserted) {
                    // Re-assert Guide LED once after first state packet for PowerA firmware variants.
                    uint8_t led[] = {0x0a, 0x20, g_seq++, 0x03, 0x00, 0x01, 0x14};
                    g_led_reasserted = 1;
                    queue_ack(d); // keep handshake flowing
                    usb_send_out(led, sizeof(led));
                }
                uint8_t b0 = d[4], b1 = d[5];
                np.buttons = (uint16_t)((b1 & 0xCF) | ((b1 & 0x30) << 4) | ((b0 & 0xF0) << 8)
                                      | (b0 & 0x04 ? 0x10 : 0) | (b0 & 0x08 ? 0x20 : 0));
                np.lt = (uint8_t)((d[6] | (d[7] << 8)) >> 2);
                np.rt = (uint8_t)((d[8] | (d[9] << 8)) >> 2);
                memcpy(&np.lx, d + 10, 8);
                got_state = 1;
            }
        }

        if (got_state) {
            int changed = 0;
            pthread_mutex_lock(&g_state_mu);
            if (memcmp(&np, &g_pad, sizeof(np)) != 0) {
                g_pad = np;
                changed = 1;
            }
            pthread_mutex_unlock(&g_state_mu);

            if (changed) {
                push_pad_to_game(&np);
            }
        }
    }
    if (g_running && !g_unplugged) {
        libusb_submit_transfer(t);
    }
}

static int match_controller_interface(libusb_device *dev, int *out_proto) {
    struct libusb_config_descriptor *cfg = NULL;
    if (libusb_get_active_config_descriptor(dev, &cfg) != 0 || !cfg) {
        if (libusb_get_config_descriptor(dev, 0, &cfg) != 0 || !cfg) return 0;
    }
    int matched = 0;
    for (int i = 0; i < cfg->bNumInterfaces && !matched; i++) {
        const struct libusb_interface *iface = &cfg->interface[i];
        for (int j = 0; j < iface->num_altsetting; j++) {
            const struct libusb_interface_descriptor *alt = &iface->altsetting[j];
            if (alt->bInterfaceClass == 0xff &&
                alt->bInterfaceSubClass == 0x47 &&
                alt->bInterfaceProtocol == 0xd0) {
                if (out_proto) *out_proto = PROTO_GIP;
                matched = 1;
                break;
            }
            if (alt->bInterfaceClass == 0xff &&
                alt->bInterfaceSubClass == 0x5d &&
                alt->bInterfaceProtocol == 0x01) {
                if (out_proto) *out_proto = PROTO_X360;
                matched = 1;
                break;
            }
        }
    }
    libusb_free_config_descriptor(cfg);
    return matched;
}

static int is_known_xbox_vendor(uint16_t vid) {
    switch (vid) {
        case 0x20d6: // PowerA (Enhanced Wired, Advantage, Spectra, Fusion Pro, etc.)
        case 0x24c6: // PowerA / BDA (legacy wired Xbox One pads)
        case 0x0e6f: // PDP / Victrix / Afterglow / Rock Candy
        case 0x045e: // Microsoft Xbox 360 / One / Series
        case 0x1532: // Razer Wolverine / Tournament
        case 0x1689: // Razer Onza / Sabertooth
        case 0x10f5: // Turtle Beach Recon / Stealth / React-R
        case 0x2dc8: // 8BitDo wired Xbox & XInput
        case 0x3537: // GameSir G7 / Kaleid / XInput
        case 0x046d: // Logitech F310 / F510 / F710 (X mode)
        case 0x0738: // Mad Catz Xbox wired
        case 0x1430: // RedOctane / Guitar Hero Xbox
        case 0x12ab: // PDP / licensed Xbox
        case 0x0f0d: // Hori
        case 0x2e24: // Hyperkin
        case 0x2563: // ShanWan / EasySMX XInput
        case 0x0079: // DragonRise / generic XInput
            return 1;
        default:
            return 0;
    }
}

static int has_vendor_interface(libusb_device *dev) {
    struct libusb_config_descriptor *cfg = NULL;
    if (libusb_get_active_config_descriptor(dev, &cfg) != 0 || !cfg) {
        if (libusb_get_config_descriptor(dev, 0, &cfg) != 0 || !cfg) return 0;
    }
    int matched = 0;
    for (int i = 0; i < cfg->bNumInterfaces && !matched; i++) {
        const struct libusb_interface *iface = &cfg->interface[i];
        for (int j = 0; j < iface->num_altsetting; j++) {
            const struct libusb_interface_descriptor *alt = &iface->altsetting[j];
            if (alt->bInterfaceClass == 0xff) {
                matched = 1;
                break;
            }
        }
    }
    libusb_free_config_descriptor(cfg);
    return matched;
}

static int is_supported_device(libusb_device *dev, const struct libusb_device_descriptor *desc, int *out_proto) {
    // 1. Standard Microsoft Xbox GIP device-level class signature.
    if (desc->bDeviceClass == 0xff && desc->bDeviceSubClass == 0x47 && desc->bDeviceProtocol == 0xd0) {
        if (out_proto) *out_proto = PROTO_GIP;
        return 1;
    }
    // 2. Interface-level Xbox GIP (ff/47/d0) or Xbox 360 XInput (ff/5d/01) signature.
    if (match_controller_interface(dev, out_proto)) {
        return 1;
    }
    // 3. Fallback for PowerA / BDA Xbox wired controllers exposing a vendor-specific interface
    //    (skips pure-HID Switch controllers sharing VID 0x20d6).
    if ((desc->idVendor == 0x20d6 || desc->idVendor == 0x24c6) &&
        (desc->bDeviceClass == 0xff || has_vendor_interface(dev))) {
        if (out_proto) *out_proto = PROTO_GIP;
        return 1;
    }
    // 4. Other known Xbox vendors using vendor-specific device class.
    if (is_known_xbox_vendor(desc->idVendor) && desc->bDeviceClass == 0xff) {
        if (out_proto) *out_proto = PROTO_GIP;
        return 1;
    }
    return 0;
}

static libusb_device_handle *open_gip_controller(libusb_context *ctx, char *info, size_t info_sz) {
    libusb_device **list = NULL;
    ssize_t cnt = libusb_get_device_list(ctx, &list);
    if (cnt < 0 || !list) return NULL;
    libusb_device_handle *found = NULL;

    for (ssize_t i = 0; i < cnt; i++) {
        struct libusb_device_descriptor desc;
        if (libusb_get_device_descriptor(list[i], &desc) != 0) continue;
        int proto = PROTO_GIP;
        if (!is_supported_device(list[i], &desc, &proto)) continue;
        if (libusb_open(list[i], &found) == 0 && found) {
            g_proto = proto;
            unsigned char prod[128] = {0};
            if (desc.iProduct) {
                libusb_get_string_descriptor_ascii(found, desc.iProduct, prod, sizeof(prod) - 1);
            }
            snprintf(info, info_sz, "%s (%04x:%04x)",
                     prod[0] ? (const char *)prod : (proto == PROTO_X360 ? "Xbox 360 XInput Controller" : "Xbox GIP Controller"),
                     desc.idVendor, desc.idProduct);
            break;
        }
    }
    libusb_free_device_list(list, 1);
    return found;
}

static int discover_gip_endpoints(libusb_device *dev) {
    struct libusb_config_descriptor *cfg = NULL;
    if (libusb_get_config_descriptor(dev, 0, &cfg) != 0 || !cfg) return 0;
    int found_ctrl = 0;
    g_has_audio_ep = 0;

    // Pass 1: strict protocol interface (GIP ff/47/d0 or X360 ff/5d/01)
    // Pass 2: fallback to any vendor-specific (0xff) interrupt IN/OUT interface.
    for (int pass = 0; pass < 2; pass++) {
        for (int i = 0; i < cfg->bNumInterfaces; i++) {
            const struct libusb_interface *iface = &cfg->interface[i];
            for (int j = 0; j < iface->num_altsetting; j++) {
                const struct libusb_interface_descriptor *alt = &iface->altsetting[j];
                int is_gip = (alt->bInterfaceClass == 0xff &&
                              alt->bInterfaceSubClass == 0x47 &&
                              alt->bInterfaceProtocol == 0xd0);
                int is_x360 = (alt->bInterfaceClass == 0xff &&
                               alt->bInterfaceSubClass == 0x5d &&
                               alt->bInterfaceProtocol == 0x01);
                int is_vendor = (alt->bInterfaceClass == 0xff);
                if (pass == 0 && !is_gip && !is_x360) continue;
                if (pass == 1 && !is_vendor) continue;

                uint8_t ep_in = 0, ep_out = 0;
                for (int e = 0; e < alt->bNumEndpoints; e++) {
                    const struct libusb_endpoint_descriptor *ep = &alt->endpoint[e];
                    uint8_t type = ep->bmAttributes & 0x03;
                    if (type == LIBUSB_TRANSFER_TYPE_INTERRUPT) {
                        if ((ep->bEndpointAddress & 0x80) && !ep_in) ep_in = ep->bEndpointAddress;
                        if (!(ep->bEndpointAddress & 0x80) && !ep_out) ep_out = ep->bEndpointAddress;
                    } else if (type == LIBUSB_TRANSFER_TYPE_ISOCHRONOUS &&
                               !(ep->bEndpointAddress & 0x80) && !g_has_audio_ep) {
                        g_audio_iface = alt->bInterfaceNumber;
                        g_audio_alt = alt->bAlternateSetting;
                        g_audio_ep_out = ep->bEndpointAddress;
                        g_has_audio_ep = 1;
                    }
                }
                if (!found_ctrl && ep_in && ep_out) {
                    g_iface = alt->bInterfaceNumber;
                    g_ep_in = ep_in;
                    g_ep_out = ep_out;
                    found_ctrl = 1;
                }
            }
        }
    }
    libusb_free_config_descriptor(cfg);
    return found_ctrl;
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    int want_audio = (argc > 1 && !strcmp(argv[1], "audio"));

    g_udp = socket(AF_INET, SOCK_DGRAM, 0);
    if (g_udp < 0) return 1;
    struct sockaddr_in a = {0};
    a.sin_family = AF_INET;
    a.sin_port = htons(PADBRIDGE_PORT);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(g_udp, (struct sockaddr *)&a, sizeof(a))) {
        puts("padbridge is already running");
        close(g_udp);
        return 1;
    }

    libusb_context *ctx = NULL;
    if (libusb_init(&ctx) != 0) {
        close(g_udp);
        return 1;
    }

    pthread_t th_udp;
    pthread_create(&th_udp, NULL, udp_thread, NULL);

    int waited = 0;
    while (g_running) {
        char dev_info[192] = {0};
        g_dev = open_gip_controller(ctx, dev_info, sizeof(dev_info));
        if (!g_dev) {
            if (!waited) {
                puts("Waiting for wired Xbox / XInput controller...");
                waited = 1;
            }
            usleep(400000);
            continue;
        }
        waited = 0;
        g_unplugged = 0;
        g_led_reasserted = 0;

        discover_gip_endpoints(libusb_get_device(g_dev));
        libusb_set_auto_detach_kernel_driver(g_dev, 1);
        libusb_set_configuration(g_dev, 1);
        if (libusb_claim_interface(g_dev, g_iface) != 0) {
            puts("controller is busy: close xboxmap or another mapper first");
            libusb_close(g_dev);
            g_dev = NULL;
            usleep(1000000);
            continue;
        }

        if (g_proto == PROTO_GIP) {
            uint8_t on[]   = {0x05, 0x20, g_seq++, 0x01, 0x00};
            uint8_t led[]  = {0x0a, 0x20, g_seq++, 0x03, 0x00, 0x01, 0x14};
            uint8_t done[] = {0x06, 0x20, g_seq++, 0x02, 0x01, 0x00};
            usb_send_out(on, sizeof(on));
            usb_send_out(led, sizeof(led));
            usb_send_out(done, sizeof(done));
            if (want_audio) audio_start(g_dev);
            uint8_t led2[] = {0x0a, 0x20, g_seq++, 0x03, 0x00, 0x01, 0x14};
            usb_send_out(led2, sizeof(led2));
        } else if (g_proto == PROTO_X360) {
            uint8_t led_p1[] = {0x01, 0x03, 0x06};
            usb_send_out(led_p1, sizeof(led_p1));
        }
        printf("Controller connected: %s\n", dev_info);
        printf("Bridge running (%s, if=%d in=0x%02x out=0x%02x, 8x async USB + push UDP).\n",
               g_proto == PROTO_X360 ? "X360/XInput" : "Xbox GIP",
               g_iface, g_ep_in, g_ep_out);

        pthread_t th_out;
        pthread_create(&th_out, NULL, out_thread, NULL);

        struct libusb_transfer *transfers[IN_TRANSFERS];
        uint8_t bufs[IN_TRANSFERS][64];
        for (int i = 0; i < IN_TRANSFERS; i++) {
            transfers[i] = libusb_alloc_transfer(0);
            libusb_fill_interrupt_transfer(transfers[i], g_dev, g_ep_in, bufs[i], sizeof(bufs[i]),
                                           on_in_transfer, NULL, 0);
            libusb_submit_transfer(transfers[i]);
        }

        while (g_running && !g_unplugged) {
            struct timeval tv = {0, 16000};
            libusb_handle_events_timeout_completed(ctx, &tv, NULL);
        }

        for (int i = 0; i < IN_TRANSFERS; i++) {
            libusb_cancel_transfer(transfers[i]);
        }
        struct timeval tv = {0, 30000};
        libusb_handle_events_timeout_completed(ctx, &tv, NULL);
        for (int i = 0; i < IN_TRANSFERS; i++) {
            libusb_free_transfer(transfers[i]);
        }

        // Stop out_thread cleanly for this device session.
        int prev_running = g_running;
        g_running = 0;
        pthread_mutex_lock(&g_out_mu);
        pthread_cond_broadcast(&g_out_cv);
        pthread_mutex_unlock(&g_out_mu);
        pthread_join(th_out, NULL);
        g_running = prev_running;

        if (want_audio) audio_stop(g_dev, ctx);
        libusb_release_interface(g_dev, g_iface);
        libusb_close(g_dev);
        g_dev = NULL;
        pthread_mutex_lock(&g_state_mu);
        memset(&g_pad, 0, sizeof(g_pad));
        pthread_mutex_unlock(&g_state_mu);
    }

    pthread_join(th_udp, NULL);
    libusb_exit(ctx);
    close(g_udp);
    return 0;
}
