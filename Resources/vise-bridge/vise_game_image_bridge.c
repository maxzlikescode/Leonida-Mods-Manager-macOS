#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>
#include <stdint.h>
#include <stdio.h>
#include <wchar.h>

typedef void (*vise_set_game_image_fn)(const void *base, size_t size);

static void log_line(const char *msg) {
    HANDLE h = CreateFileW(L"vise_bridge.log",
                           FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h != INVALID_HANDLE_VALUE) {
        DWORD w = 0;
        WriteFile(h, msg, (DWORD)lstrlenA(msg), &w, NULL);
        WriteFile(h, "\r\n", 2, &w, NULL);
        CloseHandle(h);
    }
}

static void bind_game_image(void) {
    HMODULE vise = GetModuleHandleW(L"vise_core.dll");
    if (!vise) {
        log_line("vise_core.dll not loaded yet");
        return;
    }
    vise_set_game_image_fn set_img =
        (vise_set_game_image_fn)(void *)GetProcAddress(vise, "vise_core_set_game_image");
    if (!set_img) {
        log_line("vise_core_set_game_image export not found");
        return;
    }

    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPMODULE, GetCurrentProcessId());
    if (snap == INVALID_HANDLE_VALUE) {
        log_line("CreateToolhelp32Snapshot failed");
        return;
    }

    MODULEENTRY32W me;
    me.dwSize = sizeof(me);
    BYTE *bestBase = NULL;
    DWORD bestSize = 0;
    if (Module32FirstW(snap, &me)) {
        do {
            if (_wcsnicmp(me.szModule, L"winmac-image-", 13) == 0 && me.modBaseSize > bestSize) {
                bestBase = me.modBaseAddr;
                bestSize = me.modBaseSize;
            }
        } while (Module32NextW(snap, &me));
    }
    CloseHandle(snap);

    if (bestBase && bestSize >= 0x4000000) {
        set_img(bestBase, (size_t)bestSize);
        char buf[160];
        snprintf(buf, sizeof(buf), "bound vise_core_set_game_image(%p, 0x%lx)", bestBase, (unsigned long)bestSize);
        log_line(buf);
    } else {
        log_line("no large winmac-image-*.dll module found");
    }
}

BOOL APIENTRY DllMain(HMODULE hModule, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(hModule);
        bind_game_image();
    }
    return TRUE;
}
