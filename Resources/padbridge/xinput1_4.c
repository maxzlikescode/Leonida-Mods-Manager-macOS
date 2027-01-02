/* Padbridge v2.1 xinput1_4.dll — ultra-low-latency UDP XInput bridge.
 *
 * Compatible as xinput1_4.dll, xinput1_3.dll, and xinput9_1_0.dll across
 * CrossOver, Whisky, WinMac, and Wine.
 *
 * Exports:
 *   XInputGetState (@2), XInputSetState (@3), XInputGetCapabilities (@4),
 *   XInputEnable (@5), XInputGetDSoundAudioDeviceGuids (@6),
 *   XInputGetBatteryInformation (@7), XInputGetKeystroke (@8),
 *   XInputGetAudioDeviceIds (@10), XInputGetStateEx (@100).
 */
#include <winsock2.h>
#include <windows.h>
#include <xinput.h>
#include <string.h>

static SRWLOCK lock = SRWLOCK_INIT;
static SOCKET sock = INVALID_SOCKET;
static XINPUT_STATE cur;
static WORD motors[2];
static WORD sent_motors[2];
static ULONGLONG last_send;
static ULONGLONG last_reply;
static int heard;

static void pump(int force_send) {            /* call with lock held */
    struct sockaddr_in a;
    XINPUT_GAMEPAD pad;
    if (sock == INVALID_SOCKET) {
        WSADATA w;
        u_long nonblock = 1;
        int rcvbuf = 65536;
        if (WSAStartup(MAKEWORD(2, 2), &w)) return;
        sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (sock == INVALID_SOCKET) return;
        ioctlsocket(sock, FIONBIO, &nonblock);
        setsockopt(sock, SOL_SOCKET, SO_RCVBUF, (const char *)&rcvbuf, sizeof(rcvbuf));
    }

    ULONGLONG now = GetTickCount64();
    int motor_changed = (motors[0] != sent_motors[0] || motors[1] != sent_motors[1]);
    if (force_send || motor_changed || (now - last_send) >= 4) {
        memset(&a, 0, sizeof a);
        a.sin_family = AF_INET;
        a.sin_port = htons(47800);
        a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        sendto(sock, (const char *)motors, sizeof motors, 0, (struct sockaddr *)&a, sizeof a);
        sent_motors[0] = motors[0];
        sent_motors[1] = motors[1];
        last_send = now;
    }

    for (int i = 0; i < 128; i++) {
        if (recv(sock, (char *)&pad, sizeof pad, 0) != sizeof pad) break;
        if (memcmp(&pad, &cur.Gamepad, sizeof pad)) {
            cur.Gamepad = pad;
            cur.dwPacketNumber++;
        }
        last_reply = now;
        heard = 1;
    }
}

static int connected(void) { return heard && GetTickCount64() - last_reply < 1500; }

DWORD WINAPI XInputGetState(DWORD user, XINPUT_STATE *state) {
    DWORD r = ERROR_DEVICE_NOT_CONNECTED;
    if (user != 0 || !state) return r;
    AcquireSRWLockExclusive(&lock);
    pump(0);
    if (connected()) { *state = cur; r = ERROR_SUCCESS; }
    ReleaseSRWLockExclusive(&lock);
    return r;
}

DWORD WINAPI XInputGetStateEx(DWORD user, XINPUT_STATE *state) {
    return XInputGetState(user, state);
}

DWORD WINAPI XInputSetState(DWORD user, XINPUT_VIBRATION *v) {
    DWORD r = ERROR_DEVICE_NOT_CONNECTED;
    if (user != 0 || !v) return r;
    AcquireSRWLockExclusive(&lock);
    motors[0] = v->wLeftMotorSpeed;
    motors[1] = v->wRightMotorSpeed;
    pump(0);
    if (connected()) r = ERROR_SUCCESS;
    ReleaseSRWLockExclusive(&lock);
    return r;
}

DWORD WINAPI XInputGetCapabilities(DWORD user, DWORD flags, XINPUT_CAPABILITIES *c) {
    XINPUT_STATE s;
    (void)flags;
    if (!c || XInputGetState(user, &s) != ERROR_SUCCESS) return ERROR_DEVICE_NOT_CONNECTED;
    memset(c, 0, sizeof *c);
    c->Type = XINPUT_DEVTYPE_GAMEPAD;
    c->SubType = XINPUT_DEVSUBTYPE_GAMEPAD;
    c->Gamepad.wButtons = 0xF3FF;
    c->Gamepad.bLeftTrigger = c->Gamepad.bRightTrigger = 255;
    c->Gamepad.sThumbLX = c->Gamepad.sThumbLY = c->Gamepad.sThumbRX = c->Gamepad.sThumbRY = 32767;
    c->Vibration.wLeftMotorSpeed = c->Vibration.wRightMotorSpeed = 65535;
    return ERROR_SUCCESS;
}

DWORD WINAPI XInputGetBatteryInformation(DWORD user, BYTE devType, XINPUT_BATTERY_INFORMATION *info) {
    XINPUT_STATE s;
    (void)devType;
    if (!info || XInputGetState(user, &s) != ERROR_SUCCESS) return ERROR_DEVICE_NOT_CONNECTED;
    info->BatteryType = BATTERY_TYPE_WIRED;
    info->BatteryLevel = BATTERY_LEVEL_FULL;
    return ERROR_SUCCESS;
}

DWORD WINAPI XInputGetKeystroke(DWORD user, DWORD reserved, PXINPUT_KEYSTROKE keystroke) {
    XINPUT_STATE s;
    (void)reserved;
    if (!keystroke || XInputGetState(user, &s) != ERROR_SUCCESS) return ERROR_DEVICE_NOT_CONNECTED;
    memset(keystroke, 0, sizeof *keystroke);
    return ERROR_EMPTY;
}

DWORD WINAPI XInputGetDSoundAudioDeviceGuids(DWORD user, GUID *render, GUID *capture) {
    if (user != 0) return ERROR_DEVICE_NOT_CONNECTED;
    if (render) memset(render, 0, sizeof *render);
    if (capture) memset(capture, 0, sizeof *capture);
    return ERROR_SUCCESS;
}

DWORD WINAPI XInputGetAudioDeviceIds(DWORD user, LPWSTR renderId, UINT *renderCount,
                                     LPWSTR captureId, UINT *captureCount) {
    if (user != 0) return ERROR_DEVICE_NOT_CONNECTED;
    if (renderCount && *renderCount > 0 && renderId) renderId[0] = L'\0';
    if (captureCount && *captureCount > 0 && captureId) captureId[0] = L'\0';
    if (renderCount) *renderCount = 0;
    if (captureCount) *captureCount = 0;
    return ERROR_SUCCESS;
}

void WINAPI XInputEnable(BOOL on) { (void)on; }
