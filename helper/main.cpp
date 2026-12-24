// ZC Camcorder helper. Takes finished pictures from the game through shared textures, records the game's sound
// and writes both to an MP4 in Videos\ZC Camcorder.
#define WIN32_LEAN_AND_MEAN
#include <initguid.h>
#include <windows.h>
#include <mmsystem.h>
#include <knownfolders.h>
#include <shlobj.h>
#include <tlhelp32.h>
#include <d3d11.h>
#include <dxgi.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <algorithm>
#include <cstdarg>
#include <cstdio>
#include <string>
#include <vector>
#include "picture.h"

static FILE* logFile;
static void say(const char* format, ...) {
  if (!logFile) return;
  SYSTEMTIME t; GetLocalTime(&t);
  fprintf(logFile, "%02d:%02d:%02d.%03d ", t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
  va_list args; va_start(args, format); vfprintf(logFile, format, args); va_end(args);
  fputc('\n', logFile); fflush(logFile);
}

template <class T> struct Com {
  T* p = nullptr;
  Com() = default;
  Com(const Com&) = delete;
  Com& operator=(const Com&) = delete;
  ~Com() { reset(); }
  void reset() { if (p) { p->Release(); p = nullptr; } }
  T** out() { reset(); return &p; }
  void** outv() { return reinterpret_cast<void**>(out()); }
  T* operator->() const { return p; }
};

#include "sound.h"
#include "movie.h"
#include "microphone.h"

static double seconds() {
  static LARGE_INTEGER rate, start;
  if (!rate.QuadPart) { QueryPerformanceFrequency(&rate); QueryPerformanceCounter(&start); }
  LARGE_INTEGER now; QueryPerformanceCounter(&now);
  return double(now.QuadPart - start.QuadPart) / double(rate.QuadPart);
}

static DWORD gameProcess() {
  DWORD found = 0;
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  PROCESSENTRY32W e{}; e.dwSize = sizeof e;
  for (BOOL ok = Process32FirstW(snapshot, &e); ok && !found; ok = Process32NextW(snapshot, &e))
    if (!_wcsicmp(e.szExeFile, L"acs.exe")) found = e.th32ProcessID;
  CloseHandle(snapshot);
  return found;
}

// The game's textures, opened on the same graphics card -----------------------------------------------
class Pictures {
  Com<ID3D11Device> device; Com<ID3D11DeviceContext> context;
  Com<ID3D11Texture2D> shared[SLOTS], copy;
public:
  HRESULT open(const Control& c) {
    Com<IDXGIFactory1> factory;
    HRESULT hr = CreateDXGIFactory1(__uuidof(IDXGIFactory1), factory.outv());
    if (FAILED(hr)) return hr;
    HRESULT last = DXGI_ERROR_NOT_FOUND;
    Com<IDXGIAdapter1> card;
    for (UINT i = 0; SUCCEEDED(factory->EnumAdapters1(i, card.out())); i++) {  // only works on the card the game uses
      DXGI_ADAPTER_DESC1 about{}; card->GetDesc1(&about);
      last = D3D11CreateDevice(card.p, D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION, device.out(), nullptr, context.out());
      for (int s = 0; s < SLOTS && SUCCEEDED(last); s++)
        last = device->OpenSharedResource(reinterpret_cast<HANDLE>(uintptr_t(c.texture[s])), __uuidof(ID3D11Texture2D), shared[s].outv());
      say("graphics card %ls: %08lx", about.Description, (unsigned long)last);
      if (SUCCEEDED(last)) break;
    }
    if (FAILED(last)) return last;
    D3D11_TEXTURE2D_DESC d; shared[0]->GetDesc(&d);
    say("pictures: %ux%u, format %d", d.Width, d.Height, d.Format);
    if (d.Width != c.width || d.Height != c.height || d.Format != DXGI_FORMAT_R8G8B8A8_UNORM) return E_INVALIDARG;
    d.Usage = D3D11_USAGE_STAGING; d.BindFlags = 0; d.MiscFlags = 0; d.MipLevels = 1; d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    return device->CreateTexture2D(&d, nullptr, copy.out());
  }
  HRESULT read(int slot, std::vector<uint8_t>& nv12, int width, int height) {
    context->CopySubresourceRegion(copy.p, 0, 0, 0, 0, shared[slot].p, 0, nullptr);
    D3D11_MAPPED_SUBRESOURCE m;
    HRESULT hr = context->Map(copy.p, 0, D3D11_MAP_READ, 0, &m);
    if (FAILED(hr)) return hr;
    toNV12(static_cast<const uint8_t*>(m.pData), int(m.RowPitch), width, height, nv12.data());
    context->Unmap(copy.p, 0);
    return S_OK;
  }
};

// -------------------------------------------------------------------------------------------------
static std::wstring newFile() {
  PWSTR videos = nullptr; std::wstring path;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Videos, KF_FLAG_CREATE, nullptr, &videos))) path = videos;
  CoTaskMemFree(videos);
  path += L"\\ZC Camcorder";
  CreateDirectoryW(path.c_str(), nullptr);
  SYSTEMTIME t; GetLocalTime(&t); wchar_t name[64];
  swprintf(name, 64, L"\\%04d-%02d-%02d %02d-%02d-%02d.mp4", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
  return path + name;
}

class Recorder {
  Control* c; DWORD game;
  void step(const char* text) { strncpy(c->step, text, sizeof c->step - 1); }

  HRESULT record(bool& written) {
    const bool live = c->mode == Live;
    const int width = int(c->width), height = int(c->height), fps = int(c->fps);
    if (width < 64 || height < 64 || width > 7680 || height > 4320 || width % 2 || height % 2 || fps < 10 || fps > 240) return E_INVALIDARG;
    HRESULT hr;
    Pictures pictures;
    step("opening the game's pictures");
    if (FAILED(hr = pictures.open(*c))) return hr;

    Sound sound;
    if (live) { hr = sound.start(game); say("sound: %08lx", (unsigned long)hr); }  // goes on without sound if this fails

    Movie movie;
    const std::wstring path = newFile();
    WideCharToMultiByte(CP_UTF8, 0, path.c_str(), -1, c->file, sizeof c->file, nullptr, nullptr);
    step("starting the video encoder");
    hr = movie.start(path.c_str(), width, height, fps, sound.running(), true);
    say("graphics card encoder: %08lx", (unsigned long)hr);
    if (FAILED(hr)) { hr = movie.start(path.c_str(), width, height, fps, sound.running(), false); say("Windows encoder: %08lx", (unsigned long)hr); }
    if (FAILED(hr)) return hr;
    written = true;
    step("writing the video");
    c->state = Recording;

    std::vector<uint8_t> nv12(size_t(width) * height * 3 / 2);
    uint32_t last = c->published;
    int64_t index = 0, samples = 0;
    double begin = -1, heard = seconds();
    bool have = false, held = false;
    double holdStart = 0;
    CameraMicrophone microphone; std::vector<int16_t> heardSamples;
    while (c->mode != Off && seconds() - heard < 5) {
      const uint32_t beat = c->gameBeat;
      if (live && c->hold) {
        if (!held) { held = true; holdStart = seconds(); }
        if (sound.running()) sound.read([](const int16_t*, int) {});
        Sleep(1);
        if (c->gameBeat != beat) heard = seconds();
        continue;
      }
      if (held) { held = false; if (begin >= 0) begin += seconds() - holdStart; }
      const uint32_t now = c->published;
      // Live takes a picture only when the video needs one, as the game may run faster than the video
      if (now != last && (!live || !have || int64_t((seconds() - begin) * fps) + 1 > index)) {
        const double t = seconds();
        if (FAILED(hr = pictures.read(int((now - 1) % SLOTS), nv12, width, height))) return hr;
        last = now; have = true;
        if (begin < 0) { begin = t; if (sound.running()) sound.read([](const int16_t*, int) {}); }  // both start here
        if (!live) {
          if (FAILED(hr = movie.picture(index++, [&](BYTE* to) { memcpy(to, nv12.data(), nv12.size()); }))) return hr;
          c->frames = uint32_t(index);
        }
        c->taken = now;
        c->slowest = std::max(c->slowest, float((seconds() - t) * 1000));
      }
      if (live && have) {
        const int64_t due = int64_t((seconds() - begin) * fps) + 1;
        for (int n = 0; index < due; n++) {
          if (n) c->late = c->late + 1;
          if (FAILED(hr = movie.picture(index++, [&](BYTE* to) { memcpy(to, nv12.data(), nv12.size()); }))) return hr;
        }
        c->frames = uint32_t(index);
        if (sound.running()) {
          HRESULT writing = S_OK;
          hr = sound.read([&](const int16_t* data, int frames) {
            // Windows sends nothing while the program is quiet: fill longer gaps, so that sound and picture stay together
            const int64_t gap = int64_t((seconds() - begin) * RATE) - frames - samples;
            if (gap > RATE / 5) { if (SUCCEEDED(writing)) writing = movie.sound(samples, nullptr, int(gap)); samples += gap; }
            float peak = 0;
            if (data) for (int i = 0; i < frames * 2; i++) peak = std::max(peak, float(abs(data[i])) / 32768);
            c->peak = std::max(c->peak, peak);
            if (c->microphone) {
              heardSamples.assign(size_t(frames) * 2, 0);
              if (data) memcpy(heardSamples.data(), data, size_t(frames) * 4);
              microphone.process(heardSamples.data(), frames);
              data = heardSamples.data();
            }
            if (SUCCEEDED(writing)) writing = movie.sound(samples, data, frames);
            samples += frames;
          });
          if (FAILED(writing)) return writing;
          if (FAILED(hr)) { say("sound stopped: %08lx", (unsigned long)hr); sound.stop(); }
        }
      }
      Sleep(1);
      if (c->gameBeat != beat) heard = seconds();
    }
    say("pictures %u, seconds of sound %.2f, seconds of recording %.2f", c->frames, double(samples) / RATE, begin < 0 ? 0 : seconds() - begin);
    if (!index) { step("waiting for pictures from the game"); return E_ABORT; }
    c->state = Saving;
    step("finishing the file");
    return movie.finish();
  }

public:
  Recorder(Control* control, DWORD pid) : c(control), game(pid) {}
  void run() {
    HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, game);
    uint32_t beat = c->gameBeat; double beatTime = seconds();
    for (;; Sleep(10)) {
      c->helperBeat = c->helperBeat + 1;
      if (c->gameBeat != beat) { beat = c->gameBeat; beatTime = seconds(); }
      if ((process && WaitForSingleObject(process, 0) == WAIT_OBJECT_0) || seconds() - beatTime > 60) break;
      if (c->mode == Off) continue;
      c->frames = c->late = c->error = 0; c->peak = c->slowest = 0; c->taken = c->published;
      memset(c->step, 0, sizeof c->step); memset(c->file, 0, sizeof c->file);
      say("recording %s, %ux%u at %u", c->mode == Live ? "live" : "frame by frame", c->width, c->height, c->fps);
      bool written = false;
      const HRESULT hr = record(written);
      c->error = uint32_t(hr);
      c->state = SUCCEEDED(hr) ? Saved : Failed;
      say("%s while %s: %08lx | %u pictures, %u repeated, slowest %.1f ms, sound peak %.3f | %s", SUCCEEDED(hr) ? "saved" : "FAILED", c->step,
        (unsigned long)hr, c->frames, c->late, c->slowest, c->peak, c->file);
      while (c->mode != Off && seconds() - beatTime < 60) {  // until the game has seen the result
        c->helperBeat = c->helperBeat + 1;
        if (c->gameBeat != beat) { beat = c->gameBeat; beatTime = seconds(); }
        Sleep(10);
      }
      c->state = Idle;
    }
    say("the game has closed");
  }
};

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  CreateMutexW(nullptr, TRUE, L"Local\\ZCCamcorder.Helper");
  if (GetLastError() == ERROR_ALREADY_EXISTS) return 0;
  wchar_t path[MAX_PATH]; GetTempPathW(MAX_PATH, path); wcscat(path, L"ZCCamcorder.log");
  logFile = _wfopen(path, L"w");
  say("ZC Camcorder helper 0.2");
  timeBeginPeriod(1);
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HRESULT hr = MFStartup(MF_VERSION, MFSTARTUP_LITE);
  say("Windows video support: %08lx", (unsigned long)hr);
  HANDLE map = CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE, 0, sizeof(Control), L"ZCCamcorder.Control");
  auto* control = map ? static_cast<Control*>(MapViewOfFile(map, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(Control))) : nullptr;
  if (!control) return 1;
  control->state = Idle;
  Recorder(control, gameProcess()).run();
  MFShutdown();
  return 0;
}
