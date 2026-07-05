/* winmm.dll proxy for Beasts & Bumpkins: emulates CD-DA via local OGG files.
   The game does: open cdaudio; set time format tmsf; play cdaudio from N; close cdaudio.
   On real CD hardware, "close" does NOT stop playback (the drive keeps spinning the
   audio track). MCI software wrappers stop on close -> silence. This proxy keeps
   playing after close; only "stop cdaudio" (or a new "play") changes playback.
   Tracks: <dll dir>\Music\TrackNN.ogg, played looped via waveOut.
   All other winmm exports are forwarded to winmm_orig.dll via winmm.def. */
#include <windows.h>
#include <mmsystem.h>
#include <stdio.h>
#include <string.h>
#include <ctype.h>

#define STB_VORBIS_NO_PUSHDATA_API
#include "stb_vorbis.c"

static CRITICAL_SECTION cs;
static volatile LONG g_inited = 0;
static HMODULE g_hmod = NULL;

/* ---- waveOut function pointers, loaded from winmm_orig.dll ---- */
typedef MMRESULT (WINAPI *pWaveOutOpen)(LPHWAVEOUT, UINT, LPCWAVEFORMATEX, DWORD_PTR, DWORD_PTR, DWORD);
typedef MMRESULT (WINAPI *pWaveOutHdr)(HWAVEOUT, LPWAVEHDR, UINT);
typedef MMRESULT (WINAPI *pWaveOutDev)(HWAVEOUT);
static pWaveOutOpen f_open = NULL;
static pWaveOutHdr  f_prepare = NULL, f_write = NULL, f_unprepare = NULL;
static pWaveOutDev  f_reset = NULL, f_close = NULL, f_pause = NULL, f_restart = NULL;

/* ---- playback state ---- */
static HWAVEOUT g_hwo = NULL;
static WAVEHDR  g_hdr;
static short*   g_pcm = NULL;
static int      g_playing = 0;

static void ensure_init(void) {
    if (InterlockedCompareExchange(&g_inited, 1, 0) == 0) {
        InitializeCriticalSection(&cs);
        HMODULE w = LoadLibraryA("winmm_orig.dll");
        if (w) {
            f_open      = (pWaveOutOpen)GetProcAddress(w, "waveOutOpen");
            f_prepare   = (pWaveOutHdr) GetProcAddress(w, "waveOutPrepareHeader");
            f_write     = (pWaveOutHdr) GetProcAddress(w, "waveOutWrite");
            f_unprepare = (pWaveOutHdr) GetProcAddress(w, "waveOutUnprepareHeader");
            f_reset     = (pWaveOutDev) GetProcAddress(w, "waveOutReset");
            f_close     = (pWaveOutDev) GetProcAddress(w, "waveOutClose");
            f_pause     = (pWaveOutDev) GetProcAddress(w, "waveOutPause");
            f_restart   = (pWaveOutDev) GetProcAddress(w, "waveOutRestart");
        }
    }
}

#ifdef BB_LOG
static FILE* lg = NULL;
static void logline(const char* prefix, const char* s) {
    EnterCriticalSection(&cs);
    if (!lg) lg = fopen("H:\\games_nvme\\bb-dev\\work\\mci.log", "a");
    if (lg) { fprintf(lg, "%s%s\n", prefix, s ? s : "(null)"); fflush(lg); }
    LeaveCriticalSection(&cs);
}
#else
#define logline(p,s) ((void)0)
#endif

static void stop_playback(void) {
    if (g_hwo) {
        if (f_reset)     f_reset(g_hwo);
        if (f_unprepare) f_unprepare(g_hwo, &g_hdr, sizeof(g_hdr));
        if (f_close)     f_close(g_hwo);
        g_hwo = NULL;
    }
    if (g_pcm) { free(g_pcm); g_pcm = NULL; }
    g_playing = 0;
}

static void play_track(int n) {
    char dir[MAX_PATH], path[MAX_PATH];
    int ch = 0, rate = 0, frames;
    short* pcm = NULL;

    stop_playback();

    GetModuleFileNameA(g_hmod, dir, MAX_PATH);
    char* bs = strrchr(dir, '\\');
    if (bs) *bs = 0;
    _snprintf(path, MAX_PATH, "%s\\Music\\Track%02d.ogg", dir, n);

    frames = stb_vorbis_decode_filename(path, &ch, &rate, &pcm);
    if (frames <= 0 || !pcm || ch < 1) { char m[300]; _snprintf(m,sizeof(m),"   [play] decode FAILED: %s",path); logline("",m); return; }

    WAVEFORMATEX wfx;
    memset(&wfx, 0, sizeof(wfx));
    wfx.wFormatTag = WAVE_FORMAT_PCM;
    wfx.nChannels = (WORD)ch;
    wfx.nSamplesPerSec = rate;
    wfx.wBitsPerSample = 16;
    wfx.nBlockAlign = (WORD)(ch * 2);
    wfx.nAvgBytesPerSec = rate * wfx.nBlockAlign;

    if (!f_open || f_open(&g_hwo, WAVE_MAPPER, &wfx, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR) {
        g_hwo = NULL; free(pcm); logline("", "   [play] waveOutOpen FAILED"); return;
    }
    g_pcm = pcm;
    memset(&g_hdr, 0, sizeof(g_hdr));
    g_hdr.lpData = (LPSTR)g_pcm;
    g_hdr.dwBufferLength = (DWORD)frames * wfx.nBlockAlign;
    g_hdr.dwLoops = 0x7FFFFFFF;
    g_hdr.dwFlags = WHDR_BEGINLOOP | WHDR_ENDLOOP;
    f_prepare(g_hwo, &g_hdr, sizeof(g_hdr));
    if (f_write(g_hwo, &g_hdr, sizeof(g_hdr)) != MMSYSERR_NOERROR) {
        logline("", "   [play] waveOutWrite FAILED"); stop_playback(); return;
    }
    g_playing = 1;
    { char m[120]; _snprintf(m,sizeof(m),"   [play] OK Track%02d.ogg  %d Hz x%d  %.1fs (looping)", n, rate, ch, frames/(double)rate); logline("", m); }
}

/* Parse and act on cdaudio MCI string commands. Returns 1 if handled. */
static int handle_cdaudio(const char* cmd) {
    char b[512]; int i;
    if (!cmd) return 0;
    for (i = 0; cmd[i] && i < 511; i++) b[i] = (char)tolower((unsigned char)cmd[i]);
    b[i] = 0;
    if (!strstr(b, "cdaudio") && !strstr(b, " cd ") && strncmp(b, "play cd", 7) && strncmp(b, "stop cd", 7)) {
        /* not a cdaudio command we care about */
        if (!strstr(b, "cd")) return 0;
    }
    if (!strstr(b, "cd")) return 0;

    if (strstr(b, "play")) {
        const char* f = strstr(b, "from");
        int n = 2;
        if (f) { f += 4; while (*f == ' ') f++; n = atoi(f); }
        if (n < 1) n = 1;
        EnterCriticalSection(&cs); play_track(n); LeaveCriticalSection(&cs);
        return 1;
    }
    if (strstr(b, "stop") || strstr(b, "pause")) {
        EnterCriticalSection(&cs);
        if (strstr(b, "pause")) { if (g_hwo && f_pause) f_pause(g_hwo); }
        else stop_playback();
        LeaveCriticalSection(&cs);
        return 1;
    }
    /* open / set / close / status: no-op success. close MUST NOT stop playback. */
    return 1;
}

MCIERROR WINAPI mciSendStringA(LPCSTR cmd, LPSTR ret, UINT cch, HWND h) {
    ensure_init();
    logline("A: ", cmd);
    handle_cdaudio(cmd);
    if (ret && cch) ret[0] = 0;
    return 0;
}

MCIERROR WINAPI mciSendStringW(LPCWSTR cmd, LPWSTR ret, UINT cch, HWND h) {
    char buf[512];
    ensure_init();
    if (cmd) WideCharToMultiByte(CP_ACP, 0, cmd, -1, buf, sizeof(buf), NULL, NULL);
    else buf[0] = 0;
    logline("W: ", buf);
    handle_cdaudio(buf);
    if (ret && cch) ret[0] = 0;
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD reason, LPVOID p) {
    (void)p;
    if (reason == DLL_PROCESS_ATTACH) {
        g_hmod = h;
        ensure_init();
        logline("", "=== DLL_PROCESS_ATTACH (OGG player proxy active) ===");
    }
    return TRUE;
}
